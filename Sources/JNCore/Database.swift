import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct TokenUsageStat: Codable, Equatable, Sendable {
    public var count: Int
    public var lastUsedAt: Date?

    public init(count: Int, lastUsedAt: Date?) {
        self.count = count
        self.lastUsedAt = lastUsedAt
    }
}

public enum DatabaseError: LocalizedError {
    case open(String)
    case query(String)

    public var errorDescription: String? {
        switch self {
        case .open(let m): return "无法打开本地数据库：\(m)"
        case .query(let m): return "数据库查询失败：\(m)"
        }
    }
}

public final class Database {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private let encoder = JNCoding.encoder()
    private let decoder = JNCoding.decoder()
    public let path: String

    public init(path: String) throws {
        self.path = path
        if path != ":memory:" {
            let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        if sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(handle))
            throw DatabaseError.open(message)
        }
        try migrate()
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    private func migrate() throws {
        let sql = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS request_logs (
            id TEXT PRIMARY KEY,
            timestamp REAL NOT NULL,
            request_id TEXT NOT NULL,
            endpoint TEXT NOT NULL,
            client_protocol TEXT NOT NULL,
            requested_model TEXT NOT NULL,
            routed_model TEXT NOT NULL,
            provider_id TEXT,
            provider_name TEXT,
            upstream_protocol TEXT,
            status_code INTEGER NOT NULL,
            success INTEGER NOT NULL,
            latency_ms INTEGER NOT NULL,
            input_tokens INTEGER NOT NULL DEFAULT 0,
            output_tokens INTEGER NOT NULL DEFAULT 0,
            total_tokens INTEGER NOT NULL DEFAULT 0,
            cost_usd REAL NOT NULL DEFAULT 0,
            privacy_action TEXT NOT NULL DEFAULT 'none',
            privacy_hits TEXT NOT NULL DEFAULT '[]',
            error_message TEXT,
            attempts TEXT NOT NULL DEFAULT '[]',
            streamed INTEGER NOT NULL DEFAULT 0,
            token_name TEXT,
            token_prefix TEXT,
            session_key TEXT,
            request_preview TEXT,
            response_preview TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_logs_timestamp ON request_logs(timestamp DESC);
        CREATE INDEX IF NOT EXISTS idx_logs_provider ON request_logs(provider_name);
        CREATE INDEX IF NOT EXISTS idx_logs_success ON request_logs(success);
        CREATE INDEX IF NOT EXISTS idx_logs_token_prefix ON request_logs(token_prefix);
        """
        try exec(sql)
    }

    private func exec(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        var errorMessage: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &errorMessage) != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(errorMessage)
            throw DatabaseError.query(message)
        }
    }

    private func bind(_ statement: OpaquePointer?, _ values: [Any?]) {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case nil:
                sqlite3_bind_null(statement, index)
            case let value as String:
                sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT)
            case let value as Int:
                sqlite3_bind_int64(statement, index, Int64(value))
            case let value as Int64:
                sqlite3_bind_int64(statement, index, value)
            case let value as Double:
                sqlite3_bind_double(statement, index, value)
            case let value as Bool:
                sqlite3_bind_int(statement, index, value ? 1 : 0)
            default:
                sqlite3_bind_text(statement, index, "\(value)", -1, SQLITE_TRANSIENT)
            }
        }
    }

    private func query(_ sql: String, _ values: [Any?] = []) throws -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.query(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        var rows: [[String: Any]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW {
                var row: [String: Any] = [:]
                let count = sqlite3_column_count(statement)
                for column in 0..<count {
                    let name = String(cString: sqlite3_column_name(statement, column))
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER:
                        row[name] = Int(sqlite3_column_int64(statement, column))
                    case SQLITE_FLOAT:
                        row[name] = sqlite3_column_double(statement, column)
                    case SQLITE_TEXT:
                        row[name] = sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
                    case SQLITE_NULL:
                        row[name] = nil
                    default:
                        row[name] = nil
                    }
                }
                rows.append(row)
            } else if step == SQLITE_DONE {
                break
            } else {
                throw DatabaseError.query(String(cString: sqlite3_errmsg(handle)))
            }
        }
        return rows
    }

    private func run(_ sql: String, _ values: [Any?] = []) throws {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.query(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        let step = sqlite3_step(statement)
        guard step == SQLITE_DONE || step == SQLITE_ROW else {
            throw DatabaseError.query(String(cString: sqlite3_errmsg(handle)))
        }
    }

    // MARK: Logs

    public func insert(_ log: RequestLogRecord) throws {
        let privacyHits = (try? encoder.encode(log.privacyHits)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let attempts = (try? encoder.encode(log.attempts)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        try run("""
        INSERT OR REPLACE INTO request_logs (
            id, timestamp, request_id, endpoint, client_protocol, requested_model, routed_model,
            provider_id, provider_name, upstream_protocol, status_code, success, latency_ms,
            input_tokens, output_tokens, total_tokens, cost_usd, privacy_action, privacy_hits,
            error_message, attempts, streamed, token_name, token_prefix, session_key, request_preview, response_preview
        ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, [
            log.id.uuidString, log.timestamp.timeIntervalSince1970, log.requestID, log.endpoint,
            log.clientProtocol.rawValue, log.requestedModel, log.routedModel,
            log.providerID?.uuidString, log.providerName, log.upstreamProtocol?.rawValue,
            log.statusCode, log.success, log.latencyMs, log.inputTokens, log.outputTokens,
            log.totalTokens, log.costUSD, log.privacyAction.rawValue, privacyHits,
            log.errorMessage, attempts, log.streamed, log.tokenName, log.tokenPrefix,
            log.sessionKey, log.requestPreview, log.responsePreview
        ])
    }

    private func decodeLog(_ row: [String: Any]) -> RequestLogRecord? {
        guard let idString = row["id"] as? String, let id = UUID(uuidString: idString),
              let timestamp = row["timestamp"] as? Double else { return nil }
        let hits: [PrivacyLogHit] = (row["privacy_hits"] as? String).flatMap { $0.data(using: .utf8) }.flatMap { try? decoder.decode([PrivacyLogHit].self, from: $0) } ?? []
        let attempts: [AttemptRecord] = (row["attempts"] as? String).flatMap { $0.data(using: .utf8) }.flatMap { try? decoder.decode([AttemptRecord].self, from: $0) } ?? []
        return RequestLogRecord(
            id: id,
            timestamp: Date(timeIntervalSince1970: timestamp),
            requestID: row["request_id"] as? String ?? "",
            endpoint: row["endpoint"] as? String ?? "",
            clientProtocol: UpstreamProtocol(rawValue: row["client_protocol"] as? String ?? "") ?? .openAIChat,
            requestedModel: row["requested_model"] as? String ?? "",
            routedModel: row["routed_model"] as? String ?? "",
            providerID: (row["provider_id"] as? String).flatMap(UUID.init(uuidString:)),
            providerName: row["provider_name"] as? String,
            upstreamProtocol: (row["upstream_protocol"] as? String).flatMap(UpstreamProtocol.init(rawValue:)),
            statusCode: row["status_code"] as? Int ?? 0,
            success: (row["success"] as? Int ?? 0) != 0,
            latencyMs: row["latency_ms"] as? Int ?? 0,
            inputTokens: row["input_tokens"] as? Int ?? 0,
            outputTokens: row["output_tokens"] as? Int ?? 0,
            totalTokens: row["total_tokens"] as? Int ?? 0,
            costUSD: row["cost_usd"] as? Double ?? 0,
            privacyAction: PrivacyLogAction(rawValue: row["privacy_action"] as? String ?? "none") ?? .none,
            privacyHits: hits,
            errorMessage: row["error_message"] as? String,
            attempts: attempts,
            streamed: (row["streamed"] as? Int ?? 0) != 0,
            tokenName: row["token_name"] as? String,
            tokenPrefix: row["token_prefix"] as? String,
            sessionKey: row["session_key"] as? String,
            requestPreview: row["request_preview"] as? String,
            responsePreview: row["response_preview"] as? String
        )
    }

    public func logs(limit: Int = 200, search: String? = nil) throws -> [RequestLogRecord] {
        var sql = "SELECT * FROM request_logs"
        var values: [Any?] = []
        if let search = search?.trimmingCharacters(in: .whitespacesAndNewlines), !search.isEmpty {
            sql += " WHERE requested_model LIKE ? OR routed_model LIKE ? OR provider_name LIKE ? OR request_id LIKE ? OR error_message LIKE ?"
            let pattern = "%\(search)%"
            values = [pattern, pattern, pattern, pattern, pattern]
        }
        sql += " ORDER BY timestamp DESC LIMIT ?"
        values.append(limit)
        return try query(sql, values).compactMap(decodeLog)
    }

    public func clearLogs() throws {
        try run("DELETE FROM request_logs")
    }

    public func pruneLogs(olderThanDays days: Int) throws {
        let cutoff = Date().timeIntervalSince1970 - Double(max(days, 1)) * 86400
        try run("DELETE FROM request_logs WHERE timestamp < ?", [cutoff])
    }

    public func countsByTokenPrefix() throws -> [String: Int] {
        let rows = try query("SELECT token_prefix, COUNT(*) AS c FROM request_logs WHERE token_prefix IS NOT NULL GROUP BY token_prefix")
        var result: [String: Int] = [:]
        for row in rows {
            if let prefix = row["token_prefix"] as? String, let count = row["c"] as? Int { result[prefix] = count }
        }
        return result
    }

    public func tokenUsage() throws -> [String: TokenUsageStat] {
        let rows = try query("SELECT token_prefix, COUNT(*) AS c, MAX(timestamp) AS last FROM request_logs WHERE token_prefix IS NOT NULL GROUP BY token_prefix")
        var result: [String: TokenUsageStat] = [:]
        for row in rows {
            if let prefix = row["token_prefix"] as? String, let count = row["c"] as? Int {
                let last = (row["last"] as? Double).map { Date(timeIntervalSince1970: $0) }
                result[prefix] = TokenUsageStat(count: count, lastUsedAt: last)
            }
        }
        return result
    }

    // MARK: Stats

    public func stats(days: Int = 7) throws -> DashboardStats {
        let startOfDay = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        func scalar(_ sql: String, _ values: [Any?] = []) throws -> [String: Any] {
            try query(sql, values).first ?? [:]
        }
        let total = try scalar("SELECT COUNT(*) AS c, COALESCE(SUM(CASE WHEN success=1 THEN 1 ELSE 0 END),0) AS ok, COALESCE(SUM(total_tokens),0) AS tokens, COALESCE(SUM(cost_usd),0) AS cost, COALESCE(AVG(latency_ms),0) AS latency FROM request_logs")
        let today = try scalar("SELECT COUNT(*) AS c, COALESCE(SUM(total_tokens),0) AS tokens, COALESCE(SUM(cost_usd),0) AS cost FROM request_logs WHERE timestamp >= ?", [startOfDay])
        let totalRequests = total["c"] as? Int ?? 0
        let ok = total["ok"] as? Int ?? 0
        let sevenDaysAgo = startOfDay - Double(days - 1) * 86400
        let rows = try query("""
            SELECT strftime('%Y-%m-%d', timestamp, 'unixepoch', 'localtime') AS day,
                   COUNT(*) AS requests, COALESCE(SUM(total_tokens),0) AS tokens, COALESCE(SUM(cost_usd),0) AS cost
            FROM request_logs WHERE timestamp >= ? GROUP BY day ORDER BY day
        """, [sevenDaysAgo])
        var byDay: [String: DailyStat] = [:]
        for row in rows {
            guard let day = row["day"] as? String else { continue }
            byDay[day] = DailyStat(day: day, requests: row["requests"] as? Int ?? 0, tokens: row["tokens"] as? Int ?? 0, cost: row["cost"] as? Double ?? 0)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        var daily: [DailyStat] = []
        for offset in stride(from: days - 1, through: 0, by: -1) {
            let date = Date().addingTimeInterval(-Double(offset) * 86400)
            let key = formatter.string(from: date)
            daily.append(byDay[key] ?? DailyStat(day: key, requests: 0, tokens: 0, cost: 0))
        }
        return DashboardStats(
            totalRequests: totalRequests,
            todayRequests: today["c"] as? Int ?? 0,
            successRate: totalRequests > 0 ? Double(ok) / Double(totalRequests) : 0,
            totalTokens: total["tokens"] as? Int ?? 0,
            todayTokens: today["tokens"] as? Int ?? 0,
            totalCost: total["cost"] as? Double ?? 0,
            todayCost: today["cost"] as? Double ?? 0,
            avgLatencyMs: Int(total["latency"] as? Double ?? 0),
            daily: daily
        )
    }

    public func providerUsage(days: Int = 30) throws -> [ProviderUsage] {
        let since = Date().timeIntervalSince1970 - Double(days) * 86400
        let rows = try query("""
            SELECT provider_id, provider_name, COUNT(*) AS c,
                   COALESCE(SUM(CASE WHEN success=1 THEN 1 ELSE 0 END),0) AS ok,
                   COALESCE(SUM(total_tokens),0) AS tokens, COALESCE(SUM(cost_usd),0) AS cost,
                   COALESCE(AVG(latency_ms),0) AS latency
            FROM request_logs WHERE timestamp >= ? AND provider_name IS NOT NULL
            GROUP BY provider_name ORDER BY c DESC
        """, [since])
        return rows.compactMap { row in
            guard let name = row["provider_name"] as? String else { return nil }
            let count = row["c"] as? Int ?? 0
            let ok = row["ok"] as? Int ?? 0
            return ProviderUsage(
                providerID: (row["provider_id"] as? String).flatMap(UUID.init(uuidString:)),
                providerName: name,
                requests: count,
                tokens: row["tokens"] as? Int ?? 0,
                cost: row["cost"] as? Double ?? 0,
                successRate: count > 0 ? Double(ok) / Double(count) : 0,
                avgLatencyMs: Int(row["latency"] as? Double ?? 0)
            )
        }
    }
}
